#!/usr/bin/perl
#################################################################
#################################################################

use strict;

#################################################################
#################################################################
##
## base class for applyto, WIP, stubs to ensure full API

package App::IPBlockMgr::Apply;

use Class::Accessorize::All;
use base qw(Class::Accessorize::All);

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;
    my $self = $class->SUPER::new( shift || {}, @_,
            {
            'name'      => undef,
            'type'      => undef,
            }
            );

    return $self;
}

sub
start
{
    my $self = shift;
    print "Queue: ", $self->name, " Start\n";
}

sub
apply
{
    my $self = shift;
    foreach (@_)
    {
        print "Queue: ", $self->name, " add $_\n";
    }
    return 1;
}

sub
finish
{
    my $self = shift;
    print "Queue: ", $self->name, " Finish\n";
}


1;


#################################################################
#################################################################

__END__

=head1 NAME

B<ipblockmgr> - manage ip blocking

=head1 SYNOPSIS

ipblockmgr [options] --command cmd [parameters]


=head1 OPTIONS

=over 8

=back

=head1 VERSION

version 2.0


=cut

#################################################################
#################################################################


#################################################################
## vi: sw=4 et
#################################################################
