#!/usr/bin/perl
#################################################################
#################################################################

use strict;

#################################################################
#################################################################
##
## small class to track elapsed time
##
#################################################################
#################################################################

package App::IPSetMgr::Util::Timer;


use Time::HiRes qw( gettimeofday tv_interval );

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;

    my $self = {
	'st' => [gettimeofday],
	'et' => undef,
	'nm' => shift || undef,
	};
    $self = bless($self, $class);

    return $self;
}

sub
start
{
    my $self = shift;
    $self->{'st'} = [gettimeofday];
    return $self;
}

sub
__elpstr
{
    my $tm = shift;
    my $ac = shift;
    my $nm = shift;
    my $rv = $tm->[0]. '.'.  $tm->[1];
    $rv .= ' '. $ac
	if $ac;
    $rv .= ' '. $nm
	if $nm;
    return $rv;
}

sub
startstr
{
    my $self = shift;
    return __elpstr( $self->{'st'}, 'Starts', $self->{'nm'} );
}

sub
end
{
    my $self = shift;
    $self->{'et'} = [gettimeofday];
    return $self;
}

sub
elapsed
{
    my $self = shift;
    use Data::Dumper;
    print Dumper($self);

    $self->end
	if ! $self->{'et'};
    return elapsed( $self->{'st'}, $self->{'et'} );
}

sub
endstr
{
    my $self = shift;
    $self->end
	if ! $self->{'et'};
    return __elpstr( $self->{'et'}, 'Ends', $self->{'nm'} ).
	' '. tv_interval( $self->{'st'}, $self->{'et'} );
}

sub
printstart
{
    my $self = shift;
    print join( ' ', $self->startstr, @_, "\n" );
}

sub
printend
{
    my $self = shift;
    print join( ' ', $self->endstr, @_, "\n" );
}


1;


#################################################################
#################################################################


#################################################################
#################################################################


#################################################################
## vi: sw=4 et
#################################################################
